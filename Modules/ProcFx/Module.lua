local ADDON, ns = ...

local L = ns.L

-- The proc effects module: arcs of light at the sides, above or below the figure while a tracked boost is up. This file holds
-- the module and its layout item (the centre the effects are placed around); the effects themselves are in Display.lua.
-- Switched off, the layout item is hidden and the module registers no event.
local M = ns.Modules.New("procfx", {
    title = L("Proc-Effekte", "Proc effects"),
    desc = L("Leuchtbögen um die Figur, solange ein Proc aktiv ist.", "Arcs of light around the figure while a proc is active."),
    group = "combat",
    default = false,
})
ns.ProcFx = ns.ProcFx or {}
ns.ProcFx.module = M

local LAYOUT_ID = "procfx"
local PLACE = { point = "CENTER", anchor = "screen", x = 0, y = -40 }
local HOLDER_SIZE = 100

local holder

local function create()
    if holder then
        return
    end
    holder = ns.Layout.Register(LAYOUT_ID, {
        title = L("Proc-Effekte", "Proc effects"), group = "combat",
        size = { HOLDER_SIZE, HOLDER_SIZE },
        default = { point = PLACE.point, anchor = PLACE.anchor, x = PLACE.x, y = PLACE.y },
        resizable = false,
        scalable = false,
        protected = false,
    })
end

function M:OnEnable()
    create()
    holder:SetShown(not ns.Layout.IsHidden(LAYOUT_ID))
    ns.ProcFx.Start(M)
    ns.ProcFx.Cards.Manager.Enable()
end

function M:OnDisable()
    -- the cards give the answer to Crit back first: it must turn false even when the rest fails
    ns.ProcFx.Cards.Manager.Disable()
    pcall(ns.ProcFx.Stop)
    if holder then
        holder:Hide()
    end
end

-- A setting of the module (size, distance, assignments) changed.
function M:OnSettings()
    -- the list and the plan are read afresh (a profile switch or import in combat is picked up after combat)
    ns.ProcFx.Invalidate()
    ns.ProcFx.Sync()
    ns.ProcFx.Cards.Manager.Sync()
end
