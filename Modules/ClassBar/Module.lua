local ADDON, ns = ...

local C, E, DB, D, L, CBar = ns.C, ns.E, ns.DB, ns.D, ns.L, ns.CBar

-- The class bar module: class-specific resource displays (combo points, totems, the druid's extra mana bar, pet
-- happiness, soul shards). The class and capability tests decide at enable time which components exist; a class
-- without components creates no frame, registers no events and no layout item. The components stack vertically in one
-- layout item; the holder reports the size of the visible components to the layout so the editor overlay matches.
local M = ns.Modules.New("classbar", {
    title = L("Klassenleiste", "Class bar"),
    desc = L("Combopunkte, Totems, Zusatz-Mana des Druiden, Begleiter-Zufriedenheit und Seelensplitter.",
        "Combo points, totems, the druid's extra mana, pet happiness and soul shards."),
    group = "combat",
    default = true,
})
ns.ClassBar = M

local ID = "classbar"
local DEFAULT_H = 14
local PAD = 4

-- Everything the module owns lives here; tests read it through M.State().
local state = { active = false, editorOpen = false, previewing = false, alpha = 1, w = 0, h = 0 }
function M.State()
    return state
end

local function report(key, err)
    C.LogFailure(key, err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then
        handler(err)
    end
end

-- Components --------------------------------------------------------------------------------------------------------

-- True when the set of applicable components changed.
local function evaluate()
    local class, changed = CBar.Class(), false
    for i = 1, #CBar.comps do
        local comp = CBar.comps[i]
        local ok = class ~= nil and comp.applies(class) == true
        if ok ~= comp.applicable then
            comp.applicable, changed = ok, true
        end
    end
    return changed
end

local function anyApplicable()
    for i = 1, #CBar.comps do
        if CBar.comps[i].applicable then
            return true
        end
    end
    return false
end

local reflow

-- Creates a component once it applies and is switched on. Components with secure children only out of combat.
local function ensure(comp)
    if comp.frame or comp.broken or not comp.applicable or not state.content then
        return
    end
    local cfg = CBar.Cfg(comp.id)
    if not cfg or cfg.enabled ~= true then
        return
    end
    if comp.secure and C.inCombat() then
        E.AfterCombat("zui_classbar_create_" .. comp.id, function()
            ensure(comp)
            reflow()
        end)
        return
    end
    local ok, err = pcall(comp.create, state.content)
    if not ok then
        comp.broken, comp.frame = true, nil
        report("classbar." .. comp.id, err)
        return
    end
    if comp.attach then
        comp.attach(state.content)
    end
    comp.style()
    comp.update()
end

-- The holder reports its size to the layout: a changed size registers the item again.
local function holderSpec(w, h)
    local secure = false
    for i = 1, #CBar.comps do
        secure = secure or (CBar.comps[i].secure == true and CBar.comps[i].applicable == true)
    end
    return {
        title = L("Klassenleiste", "Class bar"), group = "units",
        size = { w, h },
        default = { point = "BOTTOM", anchor = "hud", x = 0, y = 250 },
        resizable = false,
        protected = secure,
    }
end

local anyBusy, visibilityMode, isPreviewing -- defined with the fade below

local function build()
    if state.holder then
        return
    end
    state.holder = ns.Layout.Register(ID, holderSpec(CBar.WIDTH, DEFAULT_H))
    state.w, state.h = CBar.WIDTH, DEFAULT_H
    local content = CreateFrame("Frame", nil, state.holder)
    content:SetAllPoints(state.holder)
    state.content = content
    ns.Visibility.Attach(ID, { frame = content, read = visibilityMode, keep = anyBusy, preview = isPreviewing })
    local bg = CreateFrame("Frame", nil, content)
    bg:SetPoint("TOPLEFT", content, "TOPLEFT", -PAD, PAD)
    bg:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", PAD, -PAD)
    D.panel(bg, { surface = "bg", shadow = false })
    ns.Kit.FamilyTrack(bg, {}) -- visual design family: plate, inner line and body behind the components (shown with the background)
    bg:Hide()
    state.bg = bg
end

-- Stacking ----------------------------------------------------------------------------------------------------------

local function sharedCfg()
    local profile = DB.profile
    local modules = profile and profile.modules
    return modules and modules.classbar
end

-- Which components take part in the stack right now. A component with secure children changes its visibility only out
-- of combat; until then it keeps the state it has.
local function layoutFlags(combat)
    for i = 1, #CBar.comps do
        local comp = CBar.comps[i]
        local want = comp.frame ~= nil and comp.applicable == true and comp.wanted() == true
        if comp.secure and comp.frame then
            if not combat then
                comp.frame:SetShown(want)
                comp.laid = want
            elseif comp.laid ~= want then
                E.AfterCombat("zui_classbar_reflow", reflow)
            end
            want = comp.laid == true
        end
        if comp.free then
            want = want and comp.inStack == true
        end
        comp.inLayout = want
    end
end

function reflow()
    local content = state.content
    if not content then
        return
    end
    layoutFlags(C.inCombat())
    local gap, W, any = CBar.Gap(), 0, false
    for i = 1, #CBar.comps do
        local comp = CBar.comps[i]
        if comp.inLayout then
            local w = comp.size()
            if w and w > W then
                W = w
            end
            any = true
        end
    end
    if W <= 0 then
        W = CBar.WIDTH
    end
    local y = 0
    for i = 1, #CBar.comps do
        local comp = CBar.comps[i]
        local frame = comp.frame
        if comp.inLayout then
            local w, h = comp.size()
            if comp.fill then
                frame:SetSize(W, h)
            end
            if not comp.static then
                frame:ClearAllPoints()
                frame:SetPoint("TOP", content, "TOP", 0, -y)
            end
            if not comp.secure then
                frame:Show()
            end
            y = y + h + gap
        elseif frame and not comp.secure and (not comp.free or comp.inStack) then
            frame:Hide()
        end
    end
    local H = any and y - gap or DEFAULT_H
    if W ~= state.w or H ~= state.h then
        state.w, state.h = W, H
        ns.Layout.Register(ID, holderSpec(W, H))
    end
    local cfg = sharedCfg()
    state.bg:SetShown(any and cfg ~= nil and cfg.background == true)
    CBar.Fade()
end

function CBar.Changed()
    E.NextFrame("zui_classbar_reflow", reflow)
end

-- Fade out of combat ------------------------------------------------------------------------------------------------------

-- Alpha only (ns.Visibility steers the content frame). In the mode "combat" a component keeps the bar visible unless it
-- says it is idle, which it can only know for readable values.
function anyBusy()
    for i = 1, #CBar.comps do
        local comp = CBar.comps[i]
        if comp.inLayout and not comp.idle() then
            return true
        end
    end
    return false
end

function visibilityMode()
    local cfg = sharedCfg()
    return cfg and cfg.visibility or "always"
end

function isPreviewing()
    return state.previewing
end

function CBar.Fade()
    if state.content then
        ns.Visibility.Refresh(ID)
    end
end

-- Updates ------------------------------------------------------------------------------------------------------------------

local function updateAll()
    for i = 1, #CBar.comps do
        local comp = CBar.comps[i]
        if comp.frame then
            comp.update()
        end
    end
end

local function flushPower()
    if not state.active then
        return
    end
    for i = 1, #CBar.comps do
        local comp = CBar.comps[i]
        if comp.power and comp.frame then
            comp.update()
        end
    end
end

M.FlushPower = flushPower

local function petRefresh()
    local comp = CBar.byId.happiness
    if state.active and comp.frame then
        comp.attach(state.content)
        comp.update()
        reflow()
    end
end

local function onPlayerUnit(_, event)
    if event == "UNIT_PET" then
        E.NextFrame("zui_classbar_pet", petRefresh)
    else
        E.NextFrame("zui_classbar_power", flushPower)
    end
end

local function onPetUnit()
    local comp = CBar.byId.happiness
    if state.active and comp.frame then
        comp.update()
    end
end

local function onTotem(_, slot)
    local comp = CBar.byId.totems
    if state.active and comp.frame then
        comp.update(slot)
    end
end

local function onBags()
    local comp = CBar.byId.shards
    if state.active and comp.frame then
        comp.onBags()
    end
end

local function onTarget()
    E.NextFrame("zui_classbar_power", flushPower)
end

local function applyRefresh()
    if not state.active then
        return
    end
    if evaluate() then
        for i = 1, #CBar.comps do
            ensure(CBar.comps[i])
        end
        M.RegisterEvents()
    end
    updateAll()
    reflow()
    M.SyncPreview()
end

local function onRefresh()
    E.NextFrame("zui_classbar_refresh", applyRefresh)
end

-- Preview and editor -------------------------------------------------------------------------------------------------------

-- Components of the player's class show sample values while the editor or a preview is open (out of combat only).
function M.SyncPreview()
    local active = ns.Preview and ns.Preview.active
    local want = (active ~= nil or state.editorOpen) and not C.fighting()
    state.previewing = want
    for i = 1, #CBar.comps do
        local comp = CBar.comps[i]
        local cfg = CBar.Cfg(comp.id)
        if comp.frame and cfg then
            local on = want and cfg.enabled == true and comp.applicable == true
            if (comp.previewing == true) ~= on then
                comp.preview(on)
            end
        end
    end
    reflow()
end

local function onPreview()
    M.SyncPreview()
end

local function onEditor(_, open)
    state.editorOpen = open == true
    M.SyncPreview()
end

-- Combat starts: the sample values go away synchronously, before anything can be protected.
local function onCombatStart()
    M.SyncPreview()
end

local function onCombatEnd()
    M.SyncPreview()
    CBar.Fade()
end

-- Events ------------------------------------------------------------------------------------------------------------------------

local GLOBAL = {
    PLAYER_TARGET_CHANGED = onTarget, COMBO_TARGET_CHANGED = onTarget, PLAYER_TOTEM_UPDATE = onTotem, BAG_UPDATE_DELAYED = onBags,
}
local REFRESH = { "PLAYER_ENTERING_WORLD", "UPDATE_SHAPESHIFT_FORM", "PLAYER_TALENT_UPDATE",
    "PLAYER_SPECIALIZATION_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED" }

-- Idempotent: called again whenever the set of components changes.
function M.RegisterEvents()
    local playerEvents, petEvents, seen = {}, {}, {}
    for i = 1, #CBar.comps do
        local comp = CBar.comps[i]
        if comp.applicable then
            for _, event in ipairs(comp.unitEvents or {}) do
                if not seen[event] then
                    seen[event] = true
                    playerEvents[#playerEvents + 1] = event
                end
            end
            for _, event in ipairs(comp.petEvents or {}) do
                if not seen[event] then
                    seen[event] = true
                    petEvents[#petEvents + 1] = event
                end
            end
            for _, event in ipairs(comp.globalEvents or {}) do
                M:On(event, GLOBAL[event])
            end
        end
    end
    if #playerEvents > 0 then
        state.evPlayer = state.evPlayer or CreateFrame("Frame")
        E.UnitEvents(state.evPlayer, ID, "player", playerEvents, onPlayerUnit)
    end
    if #petEvents > 0 then
        state.evPet = state.evPet or CreateFrame("Frame")
        E.UnitEvents(state.evPet, ID, "pet", petEvents, onPetUnit)
    end
end

-- Enable and disable -----------------------------------------------------------------------------------------------------------

function M:OnEnable()
    evaluate()
    if not anyApplicable() then
        return
    end
    build()
    state.content:Show()
    for i = 1, #CBar.comps do
        ensure(CBar.comps[i])
    end
    state.active = true
    if ns.TotemRange then
        ns.TotemRange.Start()
    end
    M.RegisterEvents()
    for _, event in ipairs(REFRESH) do
        self:On(event, onRefresh)
    end
    self:On("ZUI_PREVIEW", onPreview)
    self:On("ZUI_EDITOR", onEditor)
    self:On("PLAYER_REGEN_DISABLED", onCombatStart)
    self:On("PLAYER_REGEN_ENABLED", onCombatEnd)
    state.editorOpen = ns.Editor and ns.Editor.IsOpen and ns.Editor.IsOpen() == true or false
    updateAll()
    M.SyncPreview()
end

function M:OnDisable()
    state.active = false
    if ns.TotemRange then
        ns.TotemRange.Stop()
    end
    if state.content then
        state.content:Hide()
    end
    local pet = CBar.byId.happiness
    if pet.frame then
        pet.frame:Hide()
        pet.shownNow = nil -- the cached visibility is stale now; the next setState shows the marker again
    end
end

-- Settings ---------------------------------------------------------------------------------------------------------------------

local TOTEM_LAYOUT = { size = true, spacing = true, destroyOnRightClick = true }

local function applyComp(comp, rest)
    ensure(comp)
    if not comp.frame then
        return
    end
    comp.style()
    if comp.secure and (rest == nil or rest == "" or TOTEM_LAYOUT[rest]) then
        comp.relayout()
    end
    comp.update()
end

function M:OnSettings(path)
    if not state.content then
        return
    end
    if not path then
        for i = 1, #CBar.comps do
            applyComp(CBar.comps[i])
        end
        reflow()
        return
    end
    local key, rest = string.match(path, "^modules%.classbar%.([^%.]+)%.?(.*)$")
    if not key then
        return
    end
    local comp = CBar.byId[key]
    if comp then
        applyComp(comp, rest)
        if key == "totems" and rest == "markRange" and ns.TotemRange then
            ns.TotemRange.Refresh()
        end
        if comp.id == "happiness" and comp.frame then
            comp.attach(state.content)
        end
        reflow()
    elseif key == "visibility" or key == "background" then
        reflow()
    end
end

local function restyleAll()
    if not state.content then
        return
    end
    for i = 1, #CBar.comps do
        local comp = CBar.comps[i]
        if comp.frame then
            comp.style()
        end
    end
    reflow()
end

function M:OnTheme()
    restyleAll()
end

function M:OnPerf()
    restyleAll()
end

-- The layout changed: the pet frame may have appeared or gone.
function M:OnLayout()
    local comp = CBar.byId.happiness
    if state.content and comp.frame then
        comp.attach(state.content)
        reflow()
    end
end
