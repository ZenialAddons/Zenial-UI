local ADDON, ns = ...

local C, L = ns.C, ns.L
local TT = ns.TT

-- The tooltip module: restyles Blizzard's tooltips (panel, fonts, health bar, unit colours, item quality border, anchor).
-- Everything is a post-hook or a post call, installed once at enable; ZenialUI never replaces a tooltip function. There is
-- no OnDisable: switching the module off takes a reload.
local M = ns.Modules.New("tooltip", {
    title = L("Tooltips", "Tooltips"),
    desc = L("Gestaltet Tooltips: schlanker Rahmen, Schrift, Einheitenfarben, Rand nach Qualität und frei wählbare Position.",
        "Restyles tooltips: slim frame, font, unit colours, border by quality and a position of your choice."),
    group = "interface",
    default = true,
    conflicts = { "TipTac", "ElvUI" },
})
ns.TooltipMod = M

local function hook(name, key, fn)
    C.guard("tooltip.hook." .. key, function()
        _G.hooksecurefunc(name, fn)
        return true
    end)
end

local function install()
    if TT.state.hooked then
        return
    end
    TT.state.hooked = true
    local processor, kinds = _G.TooltipDataProcessor, _G.Enum.TooltipDataType
    C.guard("tooltip.hook.calls", function()
        processor.AddTooltipPostCall(kinds.Unit, TT.OnUnit)
        processor.AddTooltipPostCall(kinds.Item, TT.OnItem)
        return true
    end)
    if type(_G.hooksecurefunc) ~= "function" then
        return
    end
    if type(_G.SharedTooltip_SetBackdropStyle) == "function" then
        hook("SharedTooltip_SetBackdropStyle", "style", function(tooltip)
            if TT.Active() then
                TT.Skin(tooltip)
            end
        end)
    end
    if type(_G.GameTooltip_SetDefaultAnchor) == "function" then
        hook("GameTooltip_SetDefaultAnchor", "anchor", TT.OnDefaultAnchor)
    end
    if type(_G.HealthBar_OnValueChanged) == "function" then
        hook("HealthBar_OnValueChanged", "bar", TT.OnBarValue)
    end
    local tip = _G.GameTooltip
    if type(tip.HookScript) == "function" then
        C.guard("tooltip.hook.show", function()
            tip:HookScript("OnShow", TT.OnShow)
            return true
        end)
    end
end

local function requireClient()
    local missing = {}
    if type(_G.GameTooltip) ~= "table" then
        missing[#missing + 1] = "GameTooltip"
    end
    local processor = _G.TooltipDataProcessor
    if type(processor) ~= "table" or type(processor.AddTooltipPostCall) ~= "function" then
        missing[#missing + 1] = "TooltipDataProcessor.AddTooltipPostCall"
    end
    if type(_G.Enum) ~= "table" or type(_G.Enum.TooltipDataType) ~= "table" then
        missing[#missing + 1] = "Enum.TooltipDataType"
    end
    if #missing > 0 then
        error(string.format(L("Dem Client fehlen Funktionen: %s", "The client lacks functions: %s"),
            table.concat(missing, ", ")))
    end
end

-- What a setting changes: the font scale the fonts, the health bar mode the bar, the anchor the layout item. The other
-- settings are read by the hooks when they run.
local function apply(path)
    local key = path and string.match(path, "^modules%.tooltip%.(.+)$")
    if key == nil or key == "fontScale" then
        TT.ApplyFonts()
    end
    if key == nil or key == "healthBar" then
        TT.ApplyBar()
    end
    if key == nil or key == "anchor" then
        if TT.Cfg().anchor == "fixed" then
            TT.EnsureHolder()
        end
    end
end

function M:OnEnable()
    requireClient()
    install()
    TT.SkinAll()
    apply()
end

function M:OnSettings(path)
    local ok, err = pcall(apply, path)
    if not ok then
        C.LogFailure("tooltip.apply", err)
    end
end

function M:OnTheme()
    TT.ApplyBar()
end
M.OnPerf = M.OnTheme
