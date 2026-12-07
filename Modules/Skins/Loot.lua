local ADDON, ns = ...

local C, E = ns.C, ns.E
local Kit, SK = ns.Kit, ns.Skins

local type, ipairs, pairs = type, ipairs, pairs

-- Area "loot": the loot window (LootFrame, Blizzard_UIPanels_Game/Mainline/LootFrame.lua and .xml). The window is an
-- Edit Mode system with a ScrollBox of reused row frames; it is restyled where it is: a panel behind it, a hairline
-- border in the quality colour on every row, design fonts. The rows are styled when the ScrollBox has initialised one
-- (its OnInitializedFrame event), so reused rows are styled again and nothing stacks: the panel and the border of a row
-- exist once. The group loot roll frames (GroupLootFrame1..4, GroupLootContainer) belong to the lootroll module of
-- ZenialUI or of ZenialUtility and are not referenced here at all.
local AREA = "loot"

local PANEL_ART = { "NineSlice", "Bg" }                      -- DefaultPanelFlatTemplate: the panel's border and background
local ROW_ART = { "NameFrame", "BorderFrame", "QualityStripe" } -- LootFrameElementTemplate / LootFrameItemElementTemplate
local MIN_TINT = 2                                           -- Enum.ItemQuality.Uncommon: white and grey rows keep the line colour

local state = { rows = setmetatable({}, { __mode = "k" }), owner = {} }

local function lootFrame()
    local frame = _G.LootFrame
    return type(frame) == "table" and frame or nil
end

local function scrollBox()
    local frame = lootFrame()
    return frame and type(frame.ScrollBox) == "table" and frame.ScrollBox or nil
end

-- The quality of a row: the client's own accessor of its element data (LootFrameBaseElementMixin:GetQuality).
local function qualityOf(row)
    if type(row.GetQuality) ~= "function" then
        return nil
    end
    local quality = row:GetQuality()
    if type(quality) == "number" and not C.secret(quality) then
        return quality
    end
end

local function tint(rec, row)
    local quality = qualityOf(row)
    if quality and quality >= MIN_TINT and type(_G.C_Item) == "table" and type(_G.C_Item.GetItemQualityColor) == "function" then
        local r, g, b = _G.C_Item.GetItemQualityColor(quality)
        if type(r) == "number" and type(g) == "number" and type(b) == "number" then
            rec.panel:SetBorderColor(r, g, b, 1)
            return
        end
    end
    rec.panel:SetBorderColor(nil)
end

local function style(row)
    if type(row) ~= "table" then
        return
    end
    local rec = state.rows[row]
    if not rec then
        if C.inCombat() then
            return E.AfterCombat("zui_skins_loot", function()
                if SK.Switch(AREA) then
                    SK.Run(AREA, SK.LootApplyRows)
                end
            end)
        end
        rec = {}
        rec.host, rec.panel = Kit.Host(row, { surface = "panel" })
        state.rows[row] = rec
    end
    rec.host:Show()
    for _, key in ipairs(ROW_ART) do
        Kit.HideArt(row[key], key == "NameFrame")
    end
    if type(row.Text) == "table" then
        Kit.SetFont(row.Text, "strong")
    end
    if type(row.QualityText) == "table" then
        Kit.SetFont(row.QualityText, "body")
    end
    tint(rec, row)
end

local function eachRow(fn)
    local box = scrollBox()
    if box and type(box.ForEachFrame) == "function" then
        box:ForEachFrame(fn)
    end
end

function SK.LootApplyRows()
    eachRow(style)
end

local function onInitialized(_, row)
    if SK.Active(AREA) then
        SK.Run(AREA, style, row)
    end
end

-- The window itself.
local function panel()
    local frame = lootFrame()
    if not state.host then
        state.host = Kit.Host(frame, { surface = "panel", family = true })
    end
    state.host:Show()
    for _, key in ipairs(PANEL_ART) do
        Kit.HideArt(frame[key])
    end
    local title = frame.TitleContainer
    if type(title) == "table" and type(title.TitleText) == "table" then
        Kit.SetFont(title.TitleText, "strong")
    end
end

local function install()
    local box = scrollBox()
    if not box or type(box.RegisterCallback) ~= "function" then
        error(ns.L("Dem Client fehlt das Beutefenster.", "The client lacks the loot window."))
    end
    if not state.registered then
        state.registered = true
        local events = _G.ScrollBoxListMixin and _G.ScrollBoxListMixin.Event
        box:RegisterCallback(events and events.OnInitializedFrame or "OnInitializedFrame", onInitialized, state.owner)
    end
end

local function apply()
    E.AfterCombat("zui_skins_loot_panel", function()
        if not SK.Switch(AREA) then
            return
        end
        SK.Run(AREA, function()
            panel()
            eachRow(style)
        end)
    end)
end

local function restore()
    if state.host then
        state.host:Hide()
    end
    local frame = lootFrame()
    if frame then
        for _, key in ipairs(PANEL_ART) do
            Kit.RestoreArt(frame[key])
        end
        if type(frame.TitleContainer) == "table" then
            Kit.RestoreFont(frame.TitleContainer.TitleText)
        end
    end
    for row, rec in pairs(state.rows) do
        rec.host:Hide()
        for _, key in ipairs(ROW_ART) do
            Kit.RestoreArt(row[key])
        end
        Kit.RestoreFont(row.Text)
        Kit.RestoreFont(row.QualityText)
    end
end

SK.Register(AREA, { Install = install, Apply = apply, Restore = restore })
