local ADDON, ns = ...

local C, E, DB, UF, L = ns.C, ns.E, ns.DB, ns.UF, ns.L

-- The unit frames module: player, target, target of target, focus, focus target, pet and the boss frames.
local M = ns.Modules.New("unitframes", {
    title = L("Einheitenframes", "Unit frames"),
    desc = L("Eigene Frames für Spieler, Ziel, Fokus, Begleiter und Bosse.",
        "Own frames for player, target, focus, pet and bosses."),
    group = "combat",
    default = true,
    conflicts = { "ShadowedUnitFrames", "PitBull4", "ElvUI" },
    hints = { { addon = "ZenialClassFrames",
        text = L("ZENIAL Class Frames wirkt auf diesen Frames nicht mehr.",
            "ZENIAL Class Frames no longer applies to these frames.") } },
})
ns.UnitFrames = M

local ORDER = { "player", "target", "targettarget", "pet", "focus", "focustarget", "boss" }
local KNOWN = {}
for _, unit in ipairs(ORDER) do
    KNOWN[unit] = true
end
local ELEMENTS = { "health", "power", "classification", "name", "status", "portrait", "threat", "threattext", "raidtarget", "role", "healprediction",
    "dotforecast", "lowhealth", "highlight", "manaregen", "combo", "hittext" }

local TITLE = {
    player = L("Spieler", "Player"), target = L("Ziel", "Target"), targettarget = L("Ziel des Ziels", "Target of target"),
    pet = L("Begleiter", "Pet"), focus = L("Fokus", "Focus"), focustarget = L("Fokusziel", "Focus target"),
    boss = L("Bosse", "Bosses"),
}

-- Default positions: root units (1080 high), anchored to the HUD canvas. Nothing sits in the bottom 150 units.
local PLACE = {
    player = { point = "BOTTOM", x = -150, y = 190 },
    target = { point = "BOTTOM", x = 150, y = 190 },
    targettarget = { point = "BOTTOM", x = 334, y = 202 },
    pet = { point = "BOTTOM", x = -210, y = 158 },
    focus = { point = "TOPLEFT", x = 40, y = -300 },
    focustarget = { point = "TOPLEFT", x = 228, y = -300 }, -- beside the focus frame (180 wide), 8 apart
    boss = { point = "RIGHT", x = -40, y = 60 },
}

M.frames = {} -- unit -> array of frames
M.holders = {}
M.list = {}   -- every frame of the module
local syncing = false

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

local function gap()
    local g = ns.Theme and ns.Theme.gap
    return type(g) == "number" and g or 4
end

local function holderHeight(unit, height)
    if unit == "boss" then
        local n = bossCount()
        return height * n + gap() * (n - 1)
    end
    return height
end

local function frameHeight(unit, holderH)
    if unit == "boss" then
        local n = bossCount()
        return (holderH - gap() * (n - 1)) / n
    end
    return holderH
end

local function placeBoss()
    local holder, frames = M.holders.boss, M.frames.boss
    if not holder or not frames then
        return
    end
    E.AfterCombat("zui_uf_boss_place", function()
        local fh = frameHeight("boss", holder:GetHeight())
        for i = 1, #frames do
            frames[i]:ClearAllPoints()
            frames[i]:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, -(i - 1) * (fh + gap()))
        end
    end)
end

-- The size of a frame is kept in step with the layout item: no adjustment per role or situation (the layouts differ instead).
DB.Adjust.Deny("modules.unitframes.*.width")
DB.Adjust.Deny("modules.unitframes.*.height")

-- Layout holder -> frames. The stored size of the holder drives width and height of the settings.
local function onHolderSize(unit, w, h)
    local cfg = M.db and M.db[unit]
    local frames = M.frames[unit]
    if not cfg then
        return
    end
    local fh = frameHeight(unit, h)
    syncing = true
    if math.abs(cfg.width - w) > 0.01 then
        DB.Set("modules.unitframes." .. unit .. ".width", w)
    end
    if math.abs(cfg.height - fh) > 0.01 then
        DB.Set("modules.unitframes." .. unit .. ".height", fh)
    end
    syncing = false
    if frames then
        for i = 1, #frames do
            UF.SetSize(frames[i], w, fh)
        end
        if unit == "boss" then
            placeBoss()
        end
    end
end

local function syncSize(unit)
    local item = ns.Layout.Item(unit)
    if item and item.appliedW then
        onHolderSize(unit, item.appliedW, item.appliedH)
    end
end

local function holderSpec(unit)
    local cfg = M.db[unit]
    local place = PLACE[unit]
    local count = unit == "boss" and bossCount() or 1
    local g = unit == "boss" and gap() or 0
    local big = unit == "player" or unit == "target"
    return {
        title = TITLE[unit], group = "units",
        size = { cfg.width, holderHeight(unit, cfg.height) },
        default = { point = place.point, anchor = "hud", x = place.x, y = place.y },
        resizable = true,
        minSize = { big and 120 or 80, (big and 24 or 20) * count + g * (count - 1) },
        maxSize = { big and 480 or 400, (big and 120 or 100) * count + g * (count - 1) },
        protected = true,
        onSize = function(w, h)
            onHolderSize(unit, w, h)
        end,
    }
end

-- Creates the frame(s) of one unit: holder, frames, then silences Blizzard's frame. Out of combat only.
function M.Create(unit)
    if M.frames[unit] then
        -- switched off earlier at runtime: wake the existing frames
        for i = 1, #M.frames[unit] do
            if M.frames[unit][i].zuiSuspended then
                UF.Resume(M.frames[unit][i])
            end
        end
        return
    end
    local cfg = M.db[unit]
    local holder = ns.Layout.Register(unit, holderSpec(unit))
    M.holders[unit] = holder
    if unit ~= "boss" then
        -- the layout holder carries the choice: the range, dead and offline alpha of the frames below it stay theirs
        ns.Visibility.Attach("unitframes." .. unit, {
            frame = holder,
            preview = function() return UF.PreviewMode.shown > 0 end,
            read = function()
                local own = M.db and M.db[unit]
                return own and own.visibility or "always"
            end,
        })
    end
    local keys = { unit }
    if unit == "boss" then
        keys = {}
        for i = 1, bossCount() do
            keys[i] = "boss" .. i
        end
    end
    local frames, created = {}, false
    M.frames[unit] = frames
    for i = 1, #keys do
        local ok, frame = pcall(UF.Spawn, keys[i], keys[i], holder, cfg, ELEMENTS)
        if ok then
            frames[#frames + 1] = frame
            M.list[#M.list + 1] = frame
            created = true
        else
            C.LogFailure("unitframes." .. keys[i], frame)
            report(frame)
        end
    end
    if created then
        syncSize(unit)
        if unit == "boss" then
            placeBoss()
        end
        UF.DisableBlizzard(unit)
    end
end

local function suspend(unit)
    local frames = M.frames[unit]
    for i = 1, frames and #frames or 0 do
        UF.Suspend(frames[i])
    end
end

local function forEach(unit, fn)
    local frames = M.frames[unit]
    for i = 1, frames and #frames or 0 do
        fn(frames[i])
    end
end

local function restyle(unit)
    local cfg = M.db[unit]
    forEach(unit, function(frame)
        UF.Restyle(frame, cfg)
    end)
end

local function applyEnabled(unit)
    E.AfterCombat("zui_uf_toggle_" .. unit, function()
        local cfg = M.db[unit]
        if cfg.enabled then
            local ok, err = pcall(M.Create, unit)
            if not ok then
                C.LogFailure("unitframes." .. unit, err)
                report(err)
            end
        else
            suspend(unit)
        end
    end)
end

local function applySize(unit)
    E.AfterCombat("zui_uf_resize_" .. unit, function()
        local cfg = M.db[unit]
        if M.holders[unit] and ns.Layout.Set then
            ns.Layout.Set(unit, { w = cfg.width, h = holderHeight(unit, cfg.height) })
        end
    end)
end

-- Preview ----------------------------------------------------------------------------------------------------

-- Showing or hiding a frame is protected: in combat the wish waits for the end of it.
local function syncPreview()
    if C.inCombat() then
        E.AfterCombat("zui_uf_preview_sync", syncPreview)
        return
    end
    UF.PreviewMode.Sync(M.list)
end

local function onPreview()
    syncPreview()
end

local function onEditor(_, open)
    UF.PreviewMode.editorOpen = open == true
    syncPreview()
end

local function onCombatStart()
    UF.PreviewMode.Stop(M.list)
end

-- A real unit appeared or went away while a preview is up: show the real one, or the fake one again.
local function onUnitChange()
    if UF.PreviewMode.shown > 0 or UF.PreviewMode.editorOpen then
        E.NextFrame("zui_uf_preview_sync", syncPreview)
    end
end

-- What the frames call without a guard. A client (or test double) that lacks one of these gets a clear reason on
-- the dashboard instead of a flood of errors: a feature test, never a version check. Unverified paths (curves,
-- heal prediction, models) are guarded where they are used and are not listed here.
local REQUIRED = { "UnitExists", "UnitHealth", "UnitHealthMax", "UnitHealthMissing", "UnitHealthPercent", "UnitPower",
    "UnitPowerMax", "UnitPowerMissing", "UnitPowerPercent", "UnitPowerType", "UnitName", "UnitLevel", "UnitClass",
    "UnitClassification", "UnitReaction", "UnitIsPlayer", "UnitIsConnected", "UnitIsDeadOrGhost", "UnitIsGhost",
    "UnitIsTapDenied", "UnitPlayerControlled", "UnitThreatSituation", "UnitGroupRolesAssigned", "UnitIsGroupLeader",
    "UnitIsGroupAssistant", "UnitIsPVP", "UnitAffectingCombat", "IsResting", "IsInGroup", "GetRaidTargetIndex",
    "RegisterUnitWatch", "UnregisterUnitWatch" }

local function requireClient()
    local missing = {}
    for i = 1, #REQUIRED do
        if type(_G[REQUIRED[i]]) ~= "function" then
            missing[#missing + 1] = REQUIRED[i]
        end
    end
    local probe = CreateFrame("StatusBar")
    probe:Hide()
    if type(probe.GetStatusBarTexture) ~= "function" then
        missing[#missing + 1] = "StatusBar:GetStatusBarTexture"
    end
    if #missing > 0 then
        error(string.format(L("Dem Spiel fehlen Funktionen: %s", "The game lacks functions: %s"),
            table.concat(missing, ", ")))
    end
end

-- The pet came or went: a soft-silenced Blizzard pet frame is hidden by now and can be re-parented.
local function onPetChange(...)
    onUnitChange(...)
    ns.Blizz.Retry()
end

function M:OnEnable()
    requireClient()
    for _, unit in ipairs(ORDER) do
        if self.db[unit].enabled then
            local ok, err = pcall(M.Create, unit)
            if not ok then
                C.LogFailure("unitframes." .. unit, err)
                report(err)
            end
        end
    end
    self:On("ZUI_PREVIEW", onPreview)
    self:On("ZUI_EDITOR", onEditor)
    self:On("PLAYER_REGEN_DISABLED", onCombatStart)
    self:On("PLAYER_TARGET_CHANGED", onUnitChange)
    self:On("PLAYER_FOCUS_CHANGED", onUnitChange)
    self:On("UNIT_PET", onPetChange)
    self:On("INSTANCE_ENCOUNTER_ENGAGE_UNIT", onUnitChange)
    -- the editor or a preview may already be up when the module starts
    UF.PreviewMode.editorOpen = ns.Editor and ns.Editor.IsOpen and ns.Editor.IsOpen() == true or false
    syncPreview()
end

function M:OnSettings(path)
    if syncing then
        return
    end
    if not path then
        for _, unit in ipairs(ORDER) do
            if M.frames[unit] then
                restyle(unit)
            end
            applyEnabled(unit)
        end
        return
    end
    if path == "modules.unitframes.highlightElite" then
        -- one switch for every frame
        for _, unit in ipairs(ORDER) do
            if M.frames[unit] then
                restyle(unit)
            end
        end
        return
    end
    local whole = string.match(path, "^modules%.unitframes%.([^%.]+)$")
    if whole and KNOWN[whole] then
        -- a whole unit table was reset or imported
        if M.frames[whole] then
            restyle(whole)
        end
        applyEnabled(whole)
        applySize(whole)
        return
    end
    local unit, rest = string.match(path, "^modules%.unitframes%.([^%.]+)%.(.+)$")
    if not unit or not KNOWN[unit] then
        return
    end
    if rest == "enabled" then
        applyEnabled(unit)
    elseif rest == "width" or rest == "height" then
        applySize(unit)
    elseif M.frames[unit] then
        restyle(unit)
    end
end

function M:OnTheme()
    for _, unit in ipairs(ORDER) do
        restyle(unit)
    end
    placeBoss()
end

function M:OnPerf()
    for _, unit in ipairs(ORDER) do
        restyle(unit)
    end
end

-- The active layout changed: the holders were resized by the layout; only the boss stack follows the gap.
function M:OnLayout()
    placeBoss()
    -- the side of a frame follows its place on the screen: a frame that moved over the middle is styled again
    for _, unit in ipairs(ORDER) do
        local frames = M.frames[unit]
        for i = 1, frames and #frames or 0 do
            local frame = frames[i]
            if frame.zuiGeo and frame.zuiGeo.mirror ~= nil and frame.zuiGeo.mirror ~= UF.MirrorOf(frame) then
                E.AfterCombat("zui_uf_mirror_" .. unit, function()
                    restyle(unit)
                end)
                break
            end
        end
    end
end
