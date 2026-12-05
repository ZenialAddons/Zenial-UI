local ADDON, ns = ...

local C, E, L = ns.C, ns.E, ns.L
local GF = ns.GroupFrames

local pairs, ipairs, type = pairs, ipairs, type

-- The group frames module: party and raid frames from secure group headers (Header.lua), the preview (Preview.lua)
-- and the silencing of Blizzard's frames (Blizzard.lua). There is no OnDisable: switching the module off needs a
-- reload (the secure headers cannot be destroyed).
local M = ns.Modules.New("groupframes", {
    title = L("Gruppen- und Raidframes", "Group and raid frames"),
    desc = L("Eigene Frames für Gruppe und Raid mit Rollen, Reichweite, Debuffs und eigenen Heilungseffekten.",
        "Own frames for party and raid with roles, range, debuffs and your own healing effects."),
    wizard = L("Eigene Frames mit Rollen, Reichweite und Debuffs.",
        "Own frames with roles, range and debuffs."),
    group = "combat",
    default = true,
    conflicts = { "Grid2", "VuhDo", "HealBot", "Cell", "ElvUI" },
})
GF.module = M

-- What the group frames call without a guard. A client (or test double) that lacks one gets a clear reason on the
-- dashboard instead of a flood of errors: a feature test, never a version check.
local REQUIRED = { "UnitExists", "UnitInRange", "UnitIsUnit", "UnitIsConnected", "UnitIsDeadOrGhost", "UnitIsGhost",
    "UnitName", "UnitGroupRolesAssigned", "UnitIsGroupLeader", "UnitIsGroupAssistant", "UnitThreatSituation",
    "GetNumGroupMembers", "RegisterStateDriver", "UnregisterStateDriver", "GetRaidTargetIndex" }

local function requireClient()
    local missing = {}
    for i = 1, #REQUIRED do
        if type(_G[REQUIRED[i]]) ~= "function" then
            missing[#missing + 1] = REQUIRED[i]
        end
    end
    if #missing > 0 then
        error(string.format(L("Dem Spiel fehlen Funktionen: %s", "The game lacks functions: %s"),
            table.concat(missing, ", ")))
    end
end

local function report(err)
    GF.report(err)
end

-- Headers ------------------------------------------------------------------------------------------------------------------

-- Creates the header of one kind (once) and silences Blizzard's frames when it worked. Out of combat.
local function createKind(kind)
    if GF.HasHeader(kind) then
        GF.ConfigureHeader(kind)
        return
    end
    local ok, err = pcall(GF.CreateHeader, kind)
    if ok then
        GF.DisableBlizzard(kind)
    else
        C.LogFailure("groupframes." .. kind, err)
        report(err)
    end
end

local function applyEnabled(kind)
    E.AfterCombat("zui_gf_toggle_" .. kind, function()
        if M.db[kind].enabled then
            createKind(kind)
        elseif GF.HasHeader(kind) then
            GF.ApplyDriver(kind)
        end
        GF.RefreshPreview()
    end)
end

-- Header attributes, sizes, anchors and drivers: protected, so after combat.
local function configure(kind)
    E.AfterCombat("zui_gf_configure_" .. kind, function()
        if GF.HasHeader(kind) then
            GF.ConfigureHeader(kind)
        end
        GF.RefreshPreview()
    end)
end

-- Both headers depend on the party settings that decide who shows where.
local function configureAll()
    configure("party")
    configure("raid")
end

-- The action buttons (settings: actions, the class lists in actionSpells). Their room and their secure frames change
-- protected things, so every change goes through one key after combat: the latest settings are applied once, whatever
-- changed meanwhile. The function reads the settings when it runs. It re-arranges the headers (the room of the row, GF.Spec)
-- and the preview; the secure buttons of the row hook in here (GF.Actions.Sync, Actions.lua). It never calls
-- GF.Restyle: nothing the row needs is a region of the frames.
function GF.ApplyActions()
    for _, kind in ipairs(GF.KINDS) do
        if GF.HasHeader(kind) then
            GF.ConfigureHeader(kind)
        end
    end
    if GF.Actions and GF.Actions.Sync then
        GF.Actions.Sync()
    end
    GF.RefreshPreview()
end

local function actionsChanged()
    E.AfterCombat("zui_gf_actions", GF.ApplyActions)
end

-- Visual options: only child regions change, so this runs in combat as well.
local function restyle(kind)
    GF.RestyleKind(kind)
    local frames = GF.previews[kind]
    for i = 1, #frames do
        if frames[i].zuiPreview then
            GF.Restyle(frames[i])
        end
    end
end

-- Preview ---------------------------------------------------------------------------------------------------------------------

local function syncPreview()
    if C.inCombat() then
        E.AfterCombat("zui_gf_preview_sync", syncPreview)
        return
    end
    GF.SyncPreview()
end

-- Re-arranges the preview after a protected setting changed (only while one is up).
function GF.RefreshPreview()
    if GF.previewActive and not C.inCombat() then
        GF.SyncPreview()
    end
end

local function onPreview()
    syncPreview()
end

local function onEditor(_, open)
    GF.editorOpen = open == true
    syncPreview()
end

-- Combat starts: the real headers and the real sizes come back at once (protected calls still work in this handler).
local function onCombatStart()
    GF.StopPreview()
    -- every context holder, also those of hidden member frames (their element handlers do not run)
    GF.Context.CombatStartAll()
end

-- The group changed: another bracket changes the size of the raid frames, and another set of populated raid groups
-- the columns of the group headers; both after combat when need be.
local function onRoster()
    GF.MemberTarget.UpdateTicker()
    GF.Actions.UpdateTicker()
    GF.Context.Roster()
    GF.MemberCast.Update(true)
    local slots = GF.UpdateSlots()
    if GF.UpdateBracket() then
        E.AfterCombat("zui_gf_bracket", function()
            if GF.HasHeader("raid") then
                GF.ConfigureHeader("raid")
            end
            -- the frames have another size: the action row sits at other places
            if GF.Actions.Running() or GF.Actions.Wanted() then
                GF.Actions.Sync()
            end
        end)
    elseif slots then
        E.AfterCombat("zui_gf_slots", function()
            GF.PlaceGroupHeaders()
        end)
    end
end

-- Module ------------------------------------------------------------------------------------------------------------------

function M:OnEnable()
    requireClient()
    GF.UpdateBracket()
    GF.UpdateSlots()
    for _, kind in ipairs(GF.KINDS) do
        if self.db[kind].enabled then
            createKind(kind)
        end
    end
    GF.StartClicks()
    self:On("GROUP_ROSTER_UPDATE", onRoster)
    self:On("PLAYER_ENTERING_WORLD", onRoster)
    self:On("READY_CHECK_FINISHED", GF.StartReadyHold)
    GF.LeaderTools.Register(self)
    self:On("ZUI_PREVIEW", onPreview)
    self:On("ZUI_EDITOR", onEditor)
    self:On("PLAYER_REGEN_DISABLED", onCombatStart)
    -- the editor or a preview may already be up when the module starts
    GF.editorOpen = ns.Editor and ns.Editor.IsOpen and ns.Editor.IsOpen() == true or false
    syncPreview()
    GF.MemberTarget.UpdateTicker()
    GF.MemberCast.Update()
    if self.db.leadertools.enabled then
        E.AfterCombat("zui_gf_leadertools", GF.LeaderTools.Apply)
    end
end

-- Settings that change a protected property (attributes, sizes, anchors, drivers, the room of the holder).
local PROTECTED = { width = true, height = true, spacing = true, orientation = true, growth = true,
    groupGrowth = true, sort = true, sizes = true, layoutMode = true, hideEmptyGroups = true, memberTarget = true,
    memberCast = true }
local PARTY_WIDE = { showPlayer = true, showSolo = true, useRaidStyle = true }
-- The places of the role icon, the raid marker and the debuff row: child regions only, but a move of the icons waits for the end
-- of combat like the other changes of the arrangement.
local SLOT_SETTING = { rolePosition = true, raidTargetPosition = true }

function M:OnSettings(path)
    -- the clock of the member targets follows the settings at once, in combat too (it touches nothing protected)
    GF.MemberTarget.UpdateTicker()
    GF.MemberCast.Update()
    if not path or path == "modules.groupframes" then
        for _, kind in ipairs(GF.KINDS) do
            applyEnabled(kind)
            configure(kind)
            restyle(kind)
        end
        GF.ClicksChanged()
        GF.LeaderTools.Setting("")
        actionsChanged()
        return
    end
    if string.find(path, "^modules%.groupframes%.click") then
        GF.ClicksChanged()
        return
    end
    local kind, rest = string.match(path, "^modules%.groupframes%.([^%.]+)%.?(.*)$")
    if not kind then
        return
    end
    if kind == "leadertools" then
        GF.LeaderTools.Setting(rest)
        return
    end
    if kind == "actionSpells" then
        actionsChanged()
        return
    end
    if kind ~= "party" and kind ~= "raid" then
        return
    end
    if rest == "" then
        -- a whole kind was reset or imported
        applyEnabled(kind)
        configure(kind)
        restyle(kind)
        if kind == "party" then
            configure("raid")
        end
        actionsChanged()
        return
    end
    local head = string.match(rest, "^([^%.]+)")
    if SLOT_SETTING[head] or rest == "debuffs.position" then
        if C.inCombat() then
            E.AfterCombat("zui_gf_slots_" .. kind, function()
                restyle(kind)
            end)
        else
            restyle(kind)
        end
        return
    end
    if head == "actions" then
        actionsChanged()
    elseif head == "enabled" then
        applyEnabled(kind)
    elseif PROTECTED[head] then
        configure(kind)
        restyle(kind)
    elseif kind == "party" and PARTY_WIDE[head] then
        configureAll()
        restyle("party")
        if head == "useRaidStyle" then
            actionsChanged() -- the party then follows the settings of the raid row
        end
    else
        restyle(kind)
        if kind == "party" and GF.module.db.party.useRaidStyle then
            restyle("raid")
        end
    end
end

function M:OnTheme()
    GF.LeaderTools.Restyle()
    GF.MemberCast.Restyle()
    restyle("party")
    restyle("raid")
end

function M:OnPerf()
    restyle("party")
    restyle("raid")
end

-- The active layout changed: the holders were moved by the layout, nothing else follows.
function M:OnLayout() end
