local ADDON, ns = ...

local C, L = ns.C, ns.L
local Kit, SK = ns.Kit, ns.Skins

-- The skins module: restyles five areas of Blizzard's interface (quest tracker, micro menu, loot window, alerts, mirror
-- timers). Every area has its own switch and its own circuit breaker, installs its post-hooks once when it is first
-- needed and does nothing while it is off. Nothing is created while the module is off. There is no OnDisable:
-- switching the module off takes a reload; switching an area off takes back what can be taken back (art, fonts, own
-- frames) and stops its hooks.
local M = ns.Modules.New("skins", {
    title = L("Oberflächen-Stile", "Interface skins"),
    desc = L("Gestaltet Questtracker, Mikromenü, Beutefenster, Meldungen und Spiegel-Timer im ZENIAL-Stil.",
        "Restyles the quest tracker, micro menu, loot window, alerts and mirror timers in the ZENIAL style."),
    group = "interface",
    default = true,
    conflicts = { "ElvUI" },
})
ns.SkinsMod = M

function M:OnEnable()
    SK.SetupAll()
    self:On("ZUI_SCALE_CHANGED", Kit.Rescale)
    self:On("UI_SCALE_CHANGED", Kit.Rescale)
end

-- A switch starts or takes back its area; the two options of an area only change what they name.
function M:OnSettings(path)
    local key = path and string.match(path, "^modules%.skins%.(.+)$")
    local ok, err = pcall(function()
        if key == nil then
            for _, area in ipairs(SK.AREAS) do
                SK.Refresh(area)
            end
        elseif key == "trackerBackground" then
            SK.TrackerBackground()
        elseif key == "micromenuPanel" then
            SK.MicroPanel()
        elseif SK.SETTING_AREA[key] then
            SK.Refresh(SK.SETTING_AREA[key])
        end
    end)
    if not ok then
        C.LogFailure("skins.apply", err)
    end
end

function M:OnTheme()
    for _, area in ipairs(SK.AREAS) do
        local def = SK.areas[area]
        if def and SK.Active(area) then
            SK.Run(area, def.Apply, SK.Cfg())
        end
    end
end
M.OnPerf = M.OnTheme
