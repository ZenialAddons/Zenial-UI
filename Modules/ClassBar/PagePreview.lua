local ADDON, ns = ...

local C, D, E, L, Schema, CBar = ns.C, ns.D, ns.E, ns.L, ns.Schema, ns.CBar

-- The preview strip of the class bar page: a drawn picture of the bar, because the real components exist once and belong
-- to the real bar. The components that apply to the player's class and are switched on stand on top of each other as in
-- the real bar (sizes and gap from the components' own size(), colours of the design), with sample values: three of five
-- combo points, two of the totem places, a part-filled extra mana bar, seven soul shards, a happy pet. The parts are plain
-- frames of the design system; nothing registers, listens or is protected. A class without a component gets no strip.

local MARGIN = 8
local PAD = 4          -- the background of the real bar reaches this far around the components
local COMBO_MAX, COMBO_VALUE = 5, 3
local MANA_FRACTION = 0.65
local SHARD_ICON = "Interface\\Icons\\INV_Misc_Gem_Amethyst_02"
local SHARD_COUNT = 7
local HAPPY_SIZE = 14
local TOTEM_ICONS = { "Interface\\Icons\\Spell_Nature_StrengthOfEarthTotem02", "Interface\\Icons\\Spell_Fire_SearingTotem" }

local floor, max = math.floor, math.max

-- The parts of one component, made on first use (one frame each, hidden again when the component drops out).
local build = {}

function build.combo(stage)
    local frame = CreateFrame("Frame", nil, stage.canvas)
    local bar = D.bar(frame, {})
    bar:SetAllPoints(frame)
    bar:SetMinMaxValues(0, COMBO_MAX)
    bar:SetValue(COMBO_VALUE)
    local over = CreateFrame("Frame", nil, frame)
    over:SetAllPoints(frame)
    over:SetFrameLevel(bar:GetFrameLevel() + 2)
    return { frame = frame, bar = bar, over = over, lines = {} }
end

function build.totems(stage)
    return { frame = CreateFrame("Frame", nil, stage.canvas), slots = {} }
end

function build.mana(stage)
    local frame = CreateFrame("Frame", nil, stage.canvas)
    local bar = D.bar(frame, {})
    bar:SetAllPoints(frame)
    local text = D.text(bar, "number", "tiny", "theme")
    text:SetPoint("RIGHT", bar, "RIGHT", -D.space.xs, 0)
    return { frame = frame, bar = bar, text = text }
end

function build.shards(stage)
    local frame = CreateFrame("Frame", nil, stage.canvas)
    local icon = D.icon(frame, 20)
    icon:SetPoint("LEFT", frame, "LEFT", 0, 0)
    local tex
    local item = _G.C_Item
    if type(item) == "table" and type(item.GetItemIconByID) == "function" then
        local ok, value = pcall(item.GetItemIconByID, CBar.SHARD_ITEM_ID)
        tex = ok and not C.secret(value) and value or nil
    end
    icon.tex:SetTexture(tex or SHARD_ICON)
    local text = D.text(frame, "number", "label", "theme")
    text:SetPoint("LEFT", icon, "RIGHT", D.space.xs, 0)
    text:SetText(tostring(SHARD_COUNT))
    return { frame = frame, icon = icon, text = text }
end

function build.happiness(stage)
    local frame = CreateFrame("Frame", nil, stage.canvas)
    return { frame = frame, panel = D.panel(frame, { surface = "panel", shadow = false }) }
end

-- Sizes, colours and sample values of each component.
local fill = {}

function fill.combo(part, cfg, w, h)
    part.frame:SetSize(w, h)
    D.barColor(part.bar, D.powerColor("COMBO_POINTS"))
    for i = 1, COMBO_MAX - 1 do
        local line = part.lines[i]
        if not line then
            line = D.line(part.over, true)
            part.lines[i] = line
        end
        local x = floor(w * i / COMBO_MAX + 0.5)
        line:ClearAllPoints()
        line:SetPoint("TOPLEFT", part.over, "TOPLEFT", x, 0)
        line:SetPoint("BOTTOMLEFT", part.over, "BOTTOMLEFT", x, 0)
        line:Show()
    end
end

function fill.totems(part, cfg, w, h)
    local size, spacing = cfg.size, cfg.spacing
    local n = max(1, floor((w + spacing) / (size + spacing) + 0.5))
    part.frame:SetSize(w, h)
    for i = 1, n do
        local slot = part.slots[i]
        if not slot then
            slot = { back = part.frame:CreateTexture(nil, "BACKGROUND"), icon = D.icon(part.frame, size) }
            part.slots[i] = slot
        end
        local x = (i - 1) * (size + spacing)
        slot.back:ClearAllPoints()
        slot.back:SetPoint("TOPLEFT", part.frame, "TOPLEFT", x, 0)
        slot.back:SetSize(size, size)
        slot.back:SetColorTexture(D.color("muted"))
        slot.back:SetAlpha(0.22)
        slot.back:Show()
        slot.icon:SetSize2(size)
        slot.icon:ClearAllPoints()
        slot.icon:SetPoint("TOPLEFT", part.frame, "TOPLEFT", x, 0)
        slot.icon:Show()
        local tex = TOTEM_ICONS[i]
        if tex then
            slot.icon:SetAlpha(1)
            slot.icon.tex:SetTexture(tex)
            slot.icon.cd:SetCooldown(GetTime() - 20 * i, 120)
            slot.icon.cd:SetHideCountdownNumbers(cfg.showTimer ~= true)
        else
            slot.icon:SetAlpha(0)
        end
    end
    for i = n + 1, #part.slots do
        part.slots[i].back:Hide()
        part.slots[i].icon:Hide()
    end
end

function fill.mana(part, cfg, w, h)
    part.frame:SetSize(w, h)
    D.setBar(part.bar, MANA_FRACTION * 100, 100)
    D.barColor(part.bar, D.powerColor("MANA"))
    part.text:SetShown(cfg.text == true)
    part.text:SetText(string.format("%d%%", MANA_FRACTION * 100))
end

function fill.shards(part, cfg, w, h)
    part.frame:SetSize(w, h)
    part.text:SetTextColor(D.color("text"))
end

function fill.happiness(part, cfg, w, h)
    part.frame:SetSize(w, h)
    part.panel:SetColor(D.color("success"))
end

-- The components that apply and are on, in the order of the real bar.
local function shown()
    local list = {}
    for i = 1, #CBar.comps do
        local comp = CBar.comps[i]
        local cfg = CBar.Cfg(comp.id)
        if CBar.Applies(comp.id) and cfg and cfg.enabled == true and build[comp.id] then
            list[#list + 1] = comp
        end
    end
    return list
end

local spec = {
    height = 96,
    build = function(stage)
        stage.parts = {}
        stage.bg = stage.canvas:CreateTexture(nil, "BACKGROUND")
        stage.bg:Hide()
        stage.empty = D.text(stage.canvas, "body", "small")
        stage.empty:SetPoint("CENTER", stage.canvas, "CENTER", 0, 0)
        stage.empty:SetText(L("Keine Anzeige eingeschaltet.", "No display switched on."))
        stage.empty:Hide()
    end,
    update = function(stage)
        local list = shown()
        for _, part in pairs(stage.parts) do
            part.frame:Hide()
        end
        stage.bg:Hide()
        if #list == 0 then
            stage:Fit(160, 24)
            stage.empty:SetTextColor(D.color("muted"))
            stage.empty:Show()
            return
        end
        stage.empty:Hide()
        local gap, width, y = CBar.Gap(), 0, 0
        for i = 1, #list do
            local w = list[i].size()
            if w and w > width then
                width = w
            end
        end
        if width <= 0 then
            width = CBar.WIDTH
        end
        for i = 1, #list do
            local comp = list[i]
            local w, h = comp.size()
            w = comp.fill and width or w
            local part = stage.parts[comp.id]
            if not part then
                part = build[comp.id](stage)
                stage.parts[comp.id] = part
            end
            fill[comp.id](part, CBar.Cfg(comp.id), w, h)
            part.frame:ClearAllPoints()
            part.frame:SetPoint("TOP", stage.canvas, "TOP", 0, -(MARGIN + y))
            part.frame:Show()
            y = y + h + gap
        end
        local height = y - gap
        stage:Fit(width + 2 * MARGIN, height + 2 * MARGIN)
        local cfg = ns.DB.profile and ns.DB.profile.modules and ns.DB.profile.modules.classbar
        if cfg and cfg.background == true then
            stage.bg:ClearAllPoints()
            stage.bg:SetPoint("TOPLEFT", stage.canvas, "TOPLEFT", MARGIN - PAD, -(MARGIN - PAD))
            stage.bg:SetPoint("BOTTOMRIGHT", stage.canvas, "BOTTOMRIGHT", -(MARGIN - PAD), MARGIN - PAD)
            stage.bg:SetColorTexture(D.color("bg"))
            stage.bg:Show()
        end
    end,
}

-- The class is known at load; a client that still answers nothing is asked again at login.
local function register()
    if Schema.GetPreview("classbar") then
        return true
    end
    if not CBar.AnyApplies() then
        return false
    end
    Schema.Preview("classbar", spec)
    return true
end

if not register() then
    E.On("PLAYER_LOGIN", register, "classbar.preview")
end
