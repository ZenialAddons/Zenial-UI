local ADDON, ns = ...

local L = ns.L
local RX = ns.RadialSecure

-- The radial menu module: the switch of the secure rings (Secure.lua) and their key mirror. Without an active ring (no entry in a
-- visible slot) nothing exists and nothing runs. Switched off, all rings give their keys back.
local M = ns.Modules.New("radial", {
    title = L("Radialmenü", "Radial menu"),
    desc = L("Menü aus Zaubern, Reittieren, Gegenständen und Markern, das du mit einer Taste öffnest.",
        "Menu of spells, mounts, items and markers that you open with a key."),
    group = "combat",
    default = false,
})
ns.RadialModule = M

-- Off until the module has been switched on (a module the player turned off never sets up a ring).
RX.enabled = false

function M:OnEnable()
    RX.enabled = true
    RX.SyncAll()
    RX.MirrorKeys()
end

function M:OnDisable()
    RX.enabled = false
    if ns.RadialView then
        ns.RadialView.Hide()
    end
    RX.SyncAll()
    RX.ClearAll()
end
