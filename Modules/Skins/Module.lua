local ADDON, ns = ...

local C, L = ns.C, ns.L
local Kit, SK = ns.Kit, ns.Skins

-- The skins module: restyles ten areas of Blizzard's interface (quest tracker, micro menu, loot window, alerts, mirror
-- timers, damage meter, bags, character window, spellbook and talents, professions and trainers). Every area has its own switch and its own circuit breaker, installs its post-hooks once when it is first
-- needed and does nothing while it is off. Nothing is created while the module is off. There is no OnDisable:
-- switching the module off takes a reload; switching an area off takes back what can be taken back (art, fonts, own
-- frames) and stops its hooks.
local M = ns.Modules.New("skins", {
    title = L("Fenster-Stile", "Window styles"),
    desc = L("Questtracker, Mikromenü, Beutefenster, Meldungen, Spiegel-Timer, Schadensmesser, Taschen, Charakterfenster, Zauberbuch, Talente, Berufe und Lehrer im ZENIAL-Stil. "
        .. "Der Schadensmesser muss in den Spieloptionen eingeschaltet sein, die Taschen sind die von Blizzard.",
        "Quest tracker, micro menu, loot window, alerts, mirror timers, damage meter, bags, character window, spellbook, talents, professions and trainers in the ZENIAL style. "
        .. "The damage meter has to be switched on in the game options, the bags are Blizzard's own."),
    wizard = L("Questtracker, Mikromenü, Beutefenster, Charakterfenster und mehr im ZENIAL-Stil.",
        "Quest tracker, micro menu, loot window, character window and more in the ZENIAL style."),
    group = "interface",
    default = true,
    conflicts = { "ElvUI" },
})
ns.SkinsMod = M

function M:OnEnable()
    SK.SetupAll()
    SK.trackerSystem.Enable()
    SK.meterSystem.Enable()
    self:On("ZUI_SCALE_CHANGED", Kit.Rescale)
    self:On("UI_SCALE_CHANGED", Kit.Rescale)
    -- the quest tracker's panel follows the column: its membership (layout, setting of Smart Layout) and the scale
    self:On("ZUI_LAYOUT_CHANGED", SK.TrackerPanel)
    self:On("ZUI_SCALE_CHANGED", SK.TrackerPanel)
    -- the damage meter: the same for its width and its panel (window 1 shows the column's opacity)
    self:On("ZUI_LAYOUT_CHANGED", SK.MeterPanel)
    self:On("ZUI_SETTING_CHANGED", function(_, path)
        if path == "smart" or string.sub(path or "", 1, 6) == "smart." then
            SK.TrackerPanel()
            SK.meterSystem.Relayout()
            SK.MeterPanel()
        end
    end)
end

-- A switch starts or takes back its area; the two options of an area only change what they name.
function M:OnSettings(path)
    local key = path and string.match(path, "^modules%.skins%.(.+)$")
    local ok, err = pcall(function()
        if key == nil then
            for _, area in ipairs(SK.AREAS) do
                SK.Refresh(area)
            end
        elseif key == "trackerLayout" or key == "damagemeterLayout" then
            -- the layout systems follow them (Layout/Systems.lua); whether the tracker belongs to the column changes with it
            if key == "trackerLayout" then
                SK.TrackerPanel()
            else
                SK.MeterPanel()
            end
            return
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
